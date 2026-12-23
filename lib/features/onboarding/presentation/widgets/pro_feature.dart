import 'package:flutter/material.dart';
import 'package:hamme_app/utils/constants/fonts.dart';

/// The size [text] takes when a [Text] with [style] shows it here.
Size measureText(
  BuildContext context,
  String text,
  TextStyle style, {
  double maxWidth = double.infinity,
}) {
  final painter = TextPainter(
    text: TextSpan(
      text: text,
      style: DefaultTextStyle.of(context).style.merge(style),
    ),
    textDirection: Directionality.of(context),
    textScaler: MediaQuery.textScalerOf(context),
  )..layout(maxWidth: maxWidth);
  final size = painter.size;
  painter.dispose();
  return size;
}

class ProFeature extends StatelessWidget {
  const ProFeature({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.textWidth,
  });

  final Widget icon;
  final String title;
  final String subtitle;

  /// Width of the text before it is fitted, see [widestText].
  final double textWidth;

  static const _titleStyle = TextStyle(
    fontFamily: TFonts.nunito,
    fontSize: 16,
    height: 22 / 16,
    fontWeight: FontWeight.w800,
    color: Colors.black,
  );
  static const _subtitleStyle = TextStyle(
    fontFamily: TFonts.nunito,
    fontSize: 14,
    height: 19 / 14,
    fontWeight: FontWeight.w600,
    color: Color(0xFF6D6D6D),
  );

  /// The widest line of all (title, subtitle) [rows].
  static double widestText(BuildContext context, List<(String, String)> rows) {
    var widest = 0.0;
    for (final (title, subtitle) in rows) {
      for (final (line, style) in [
        (title, _titleStyle),
        for (final line in subtitle.split('\n')) (line, _subtitleStyle),
      ]) {
        final width = measureText(context, line, style).width;
        if (width > widest) widest = width;
      }
    }
    return widest.ceilToDouble();
  }

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Container(
          width: 58,
          height: 58,
          decoration: const BoxDecoration(
            color: Colors.white,
            shape: BoxShape.circle,
          ),
          alignment: Alignment.center,
          child: icon,
        ),
        const SizedBox(width: 12),
        Expanded(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: SizedBox(
              width: textWidth,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, softWrap: false, style: _titleStyle),
                  const SizedBox(height: 2),
                  for (final line in subtitle.split('\n'))
                    Text(line, softWrap: false, style: _subtitleStyle),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}
