import 'dart:ui' as ui;

import 'package:flutter/material.dart';

/// Stand-in for an anonymous person's photo: a blurred grey person on a pale
/// circle. Never built from the real photo, so nothing can leak through.
class AnonymousPhoto extends StatelessWidget {
  const AnonymousPhoto({super.key, required this.size, this.crispEdge = true});

  final double size;

  /// Cuts the blur at the circle. Without it the circle itself fades out.
  final bool crispEdge;

  static const backgroundColor = Color(0xFFEFECE8);
  static const personColor = Color(0xFFC6C3BD);

  @override
  Widget build(BuildContext context) {
    final blurred = ImageFiltered(
      imageFilter: ui.ImageFilter.blur(
        sigmaX: size * 0.045,
        sigmaY: size * 0.045,
        tileMode: TileMode.decal,
      ),
      child: CustomPaint(size: Size.square(size), painter: _PersonPainter()),
    );
    if (!crispEdge) return blurred;
    return ClipOval(child: ColoredBox(color: Colors.white, child: blurred));
  }
}

class _PersonPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final circle = Path()..addOval(Offset.zero & size);
    final person = Paint()..color = AnonymousPhoto.personColor;
    canvas
      ..clipPath(circle)
      ..drawPath(circle, Paint()..color = AnonymousPhoto.backgroundColor)
      ..scale(size.width, size.height)
      ..drawCircle(const Offset(0.5, 0.36), 0.2, person)
      ..drawRect(const Rect.fromLTRB(0.37, 0.42, 0.63, 0.68), person)
      ..drawOval(const Rect.fromLTRB(0.12, 0.57, 0.88, 1.03), person);
  }

  @override
  bool shouldRepaint(covariant _PersonPainter oldDelegate) => false;
}
