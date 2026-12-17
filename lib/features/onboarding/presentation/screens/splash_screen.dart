import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hamme_app/providers/auth_providers.dart';
import 'package:hamme_app/utils/constants/colors.dart';
import 'package:hamme_app/utils/constants/fonts.dart';

/// Flat purple from the Figma splash frame. The native launch screens use the
/// same colour (#8951F5).
const Color splashBackgroundColor = Color(0xFF8951F5);

class SplashScreen extends ConsumerStatefulWidget {
  const SplashScreen({super.key});

  @override
  ConsumerState<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends ConsumerState<SplashScreen>
    with SingleTickerProviderStateMixin {
  late AnimationController _controller;
  late Animation<double> _animation;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1500),
    );
    _animation = CurvedAnimation(
      parent: _controller,
      curve: Curves.easeOutBack,
    );
    _controller.forward();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // The saved session couldn't be checked (offline, timeout, server error)
    // even after retries. The router keeps the user here instead of sending
    // them to onboarding, which would create a second account.
    final auth = ref.watch(authControllerProvider);
    final restoreFailed = auth.hasError && !auth.hasValue;

    return Scaffold(
      body: Container(
        width: double.infinity,
        height: double.infinity,
        color: splashBackgroundColor,
        child: Stack(
          children: [
            Center(
              child: ScaleTransition(
                scale: _animation,
                child: FadeTransition(
                  opacity: _animation,
                  child: const SplashWordmark(),
                ),
              ),
            ),
            if (restoreFailed)
              Positioned(
                left: 24,
                right: 24,
                bottom: 0,
                child: SafeArea(
                  top: false,
                  minimum: const EdgeInsets.only(bottom: 32),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Text(
                        "Couldn't connect to Hamme. Check your connection "
                        'and try again.',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: TColors.white,
                          fontFamily: TFonts.nunito,
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 16),
                      // While a retry runs the state is an error that is
                      // loading again.
                      auth.isLoading
                          ? const CircularProgressIndicator(
                            color: TColors.white,
                          )
                          : FilledButton(
                            onPressed:
                                () => ref.invalidate(authControllerProvider),
                            style: FilledButton.styleFrom(
                              backgroundColor: TColors.white,
                              foregroundColor: splashBackgroundColor,
                            ),
                            child: const Text('Retry'),
                          ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// The Hamme wordmark from the Figma splash frame "iPhone 16 - 99"
/// (Design essesntials page): white Nunito ExtraBold 48 with a soft 25% black
/// shadow, in a 176 x 65 box centred on the screen.
///
/// The native launch screens (iOS LaunchScreen.storyboard, Android
/// launch_background / values-v31) show a PNG of this same widget on the same
/// colour, so the hand-off to Flutter has no visible jump.
class SplashWordmark extends StatelessWidget {
  const SplashWordmark({super.key});

  @override
  Widget build(BuildContext context) {
    return const SizedBox(
      key: Key('splash-wordmark'),
      width: 176,
      height: 65,
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Text(
          'Hamme',
          style: TextStyle(
            fontFamily: TFonts.nunito,
            fontSize: 48,
            fontWeight: FontWeight.w800,
            height: 65 / 48,
            color: TColors.white,
            shadows: [Shadow(color: Color(0x40000000), blurRadius: 4)],
          ),
        ),
      ),
    );
  }
}
