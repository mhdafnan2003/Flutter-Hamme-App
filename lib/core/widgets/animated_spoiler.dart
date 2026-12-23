import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

/// A Telegram-style cloud of fine grains used in place of readable anonymous
/// text. It is thickest along the middle of the line and thins out softly, so
/// a few grains land just outside [width] and [height].
class AnimatedSpoiler extends StatefulWidget {
  const AnimatedSpoiler({
    super.key,
    required this.width,
    required this.height,
    required this.particleColor,
    this.semanticLabel = 'Hidden anonymous identity',
  });

  final double width;
  final double height;
  final Color particleColor;
  final String semanticLabel;

  @override
  State<AnimatedSpoiler> createState() => _AnimatedSpoilerState();
}

class _AnimatedSpoilerState extends State<AnimatedSpoiler>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late List<Float32List> _grains;

  @override
  void initState() {
    super.initState();
    _grains = _scatterGrains(Size(widget.width, widget.height));
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1700),
    )..repeat();
  }

  @override
  void didUpdateWidget(AnimatedSpoiler oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.width != widget.width || oldWidget.height != widget.height) {
      _grains = _scatterGrains(Size(widget.width, widget.height));
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: widget.semanticLabel,
      child: RepaintBoundary(
        child: CustomPaint(
          size: Size(widget.width, widget.height),
          painter: _SpoilerPainter(
            animation: _controller,
            grains: _grains,
            color: widget.particleColor,
          ),
        ),
      ),
    );
  }
}

/// Grains that twinkle together. More groups look livelier but cost one draw
/// call each.
const _groupCount = 10;

/// Grains per square pixel of the line. Raise it for a denser cover.
const _grainDensity = 2.4;

/// Places the grains once; painting only changes their strength and drift.
/// The fixed seed keeps the cloud the same on every build.
List<Float32List> _scatterGrains(Size size) {
  final random = math.Random(7);
  // Bell curve around zero.
  double spread() =>
      math.sqrt(-2 * math.log(1 - random.nextDouble())) *
      math.cos(2 * math.pi * random.nextDouble());

  final perGroup =
      (size.width * size.height * _grainDensity / _groupCount).ceil();
  return [
    for (var group = 0; group < _groupCount; group++)
      () {
        final points = Float32List(perGroup * 2);
        for (var i = 0; i < perGroup; i++) {
          double along;
          do {
            along = random.nextDouble();
          } while (random.nextDouble() > _thickness(along));
          points[i * 2] = along * size.width + spread() * 2;
          points[i * 2 + 1] = size.height * (0.5 + spread() * 0.21);
        }
        return points;
      }(),
  ];
}

/// Uneven thickness along the line, with one thinner spot like the gap between
/// two words.
double _thickness(double along) {
  final uneven = 0.82 + 0.18 * math.sin(along * 23 + 1);
  final gap = 0.9 * math.exp(-math.pow((along - 0.56) / 0.03, 2));
  return uneven * (1 - gap);
}

class _SpoilerPainter extends CustomPainter {
  _SpoilerPainter({
    required this.animation,
    required this.grains,
    required this.color,
  }) : super(repaint: animation);

  final Animation<double> animation;
  final List<Float32List> grains;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final turn = animation.value * math.pi * 2;
    final paint = Paint()..strokeCap = StrokeCap.round;
    for (var group = 0; group < grains.length; group++) {
      final phase = turn + group * math.pi * 2 / grains.length;
      final shimmer = (math.sin(phase) + 1) / 2;
      paint
        ..strokeWidth = 0.6 + (group % 3) * 0.15
        ..color = color.withValues(alpha: 0.3 + shimmer * 0.6);
      canvas
        ..save()
        ..translate(math.cos(phase) * 0.8, math.sin(phase + group) * 0.8)
        ..drawRawPoints(ui.PointMode.points, grains[group], paint)
        ..restore();
    }
  }

  @override
  bool shouldRepaint(covariant _SpoilerPainter oldDelegate) =>
      oldDelegate.color != color || oldDelegate.grains != grains;
}
