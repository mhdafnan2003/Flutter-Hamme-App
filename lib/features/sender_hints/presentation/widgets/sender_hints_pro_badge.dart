import 'package:flutter/material.dart';

import '../../../../utils/constants/fonts.dart';

/// White "PRO" pill with gradient lettering (design group "PRO", 56 × 24).
class SenderHintsProBadge extends StatelessWidget {
  const SenderHintsProBadge({super.key, this.shadow = true});

  final bool shadow;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 56,
      height: 24,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        boxShadow:
            shadow
                ? const [BoxShadow(color: Color(0x40000000), blurRadius: 3.5)]
                : null,
      ),
      child: ShaderMask(
        blendMode: BlendMode.srcIn,
        shaderCallback:
            (bounds) => const LinearGradient(
              colors: [Color(0xFFEC43E8), Color(0xFFC419F7)],
            ).createShader(bounds),
        child: const Text(
          'PRO',
          style: TextStyle(
            fontFamily: TFonts.nunito,
            fontSize: 18,
            height: 1,
            fontWeight: FontWeight.w900,
            color: Colors.white,
          ),
        ),
      ),
    );
  }
}
