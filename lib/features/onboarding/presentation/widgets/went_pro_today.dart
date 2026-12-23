import 'dart:math';

import 'package:flutter/material.dart';
import 'package:hamme_app/utils/constants/fonts.dart';

/// Switches the "went PRO today" line on the Pro page on or off.
///
/// The owner must be able to back the number up; otherwise set this to false.
const bool showWentProToday = true;

/// Fixed text: the number is never calculated, varied or made up by the app.
const String wentProTodayText = '1000+ went PRO today';

/// Overlapping letter circles and [wentProTodayText].
///
/// Only the letters and their order differ each time the page opens. They stay
/// the same while it is open.
class WentProToday extends StatefulWidget {
  const WentProToday({super.key});

  static const double height = 24;

  @override
  State<WentProToday> createState() => _WentProTodayState();
}

class _WentProTodayState extends State<WentProToday> {
  static const _colors = [
    Color(0xFFFF457E),
    Color(0xFF30E584),
    Color(0xFF4694FF),
    Color(0xFFFFDB45),
    Color(0xFFFF5353),
  ];
  static const _letters = 'NKASRMJLETCBDGP';
  static const double _circle = 24;
  static const double _step = 20;

  static String _previous = '';

  late final String _shown = _pickLetters();

  static String _pickLetters() {
    String next;
    do {
      final shuffled = _letters.split('')..shuffle(Random());
      next = shuffled.take(_colors.length).join();
    } while (next == _previous);
    return _previous = next;
  }

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: wentProTodayText,
      excludeSemantics: true,
      child: SizedBox(
        height: WentProToday.height,
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                width: _step * (_colors.length - 1) + _circle,
                height: _circle,
                child: Stack(
                  children: [
                    for (final (index, color) in _colors.indexed)
                      Positioned(
                        left: _step * index,
                        child: _LetterCircle(
                          letter: _shown[index],
                          color: color,
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              const Text(
                wentProTodayText,
                style: TextStyle(
                  fontFamily: TFonts.nunito,
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                  color: Color(0xFFB2B2B2),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _LetterCircle extends StatelessWidget {
  const _LetterCircle({required this.letter, required this.color});

  final String letter;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: _WentProTodayState._circle,
      height: _WentProTodayState._circle,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: color,
        shape: BoxShape.circle,
        border: Border.all(color: Colors.white),
      ),
      child: Text(
        letter,
        textScaler: TextScaler.noScaling,
        style: const TextStyle(
          fontFamily: TFonts.nunito,
          fontSize: 11,
          fontWeight: FontWeight.w800,
          color: Colors.white,
        ),
      ),
    );
  }
}
