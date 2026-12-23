import 'dart:async';
import 'dart:io' show File, Platform;
import 'dart:ui' as ui;
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:hamme_app/core/constants/app_constants.dart';
import 'package:hamme_app/providers/auth_providers.dart';
import 'package:hamme_app/providers/onboarding_providers.dart';
import 'package:hamme_app/utils/constants/fonts.dart';
import 'package:hamme_app/utils/constants/image_strings.dart';
import 'package:share_plus/share_plus.dart';
import 'package:path_provider/path_provider.dart';

class SharePlayingScreen extends ConsumerStatefulWidget {
  final bool autoShare;
  final String? platform;
  const SharePlayingScreen({super.key, this.autoShare = false, this.platform});

  @override
  ConsumerState<SharePlayingScreen> createState() => _SharePlayingScreenState();

  static const double _storyPixelRatio = 1.0;
  static const MethodChannel _storyChannel = MethodChannel('hamme/share_story');

  static Future<void> shareStory(
    BuildContext context,
    WidgetRef ref, {
    String? platform,
  }) async {
    try {
      final draft =
          ref.read(onboardingDraftProvider).value ?? const OnboardingDraft();
      // Instagram and Snapchat share the same artwork: both leave a place
      // for the user to add the link sticker.
      final imageBytes = await _captureStoryFromHiddenOverlay(context, draft);

      final timestamp = DateTime.now().millisecondsSinceEpoch;
      final tempDirectory = await getTemporaryDirectory();
      final tempPath = '${tempDirectory.path}/hamme_story_$timestamp.png';
      await File(tempPath).writeAsBytes(imageBytes);

      final session = ref.read(authControllerProvider).value;
      final shareCode = session?.user.shareCode;
      final shareLink = AppConstants.buildUserShareLink(shareCode);

      // Auto-copy share link to clipboard so user can paste into link sticker
      await Clipboard.setData(ClipboardData(text: shareLink));

      if (platform == 'snapchat') {
        try {
          final isInstalled =
              await _storyChannel.invokeMethod<bool>('isSnapchatInstalled') ??
              false;
          if (isInstalled) {
            // Snap Creative Kit opens the image in Snapchat's Preview editor.
            final launchResult = await _storyChannel.invokeMethod<String>(
              'shareToSnapchatStory',
              {'imagePath': tempPath, 'attributionUrl': shareLink},
            );
            if (launchResult == 'SUCCESS') return;
          }
          // Snapchat missing or Creative Kit unavailable: use the share sheet.
          // On iOS share the image alone: bundling text makes Snapchat's share
          // extension treat it as a link. The link is already on the clipboard.
          if (!context.mounted) return;
          await SharePlus.instance.share(
            ShareParams(
              files: [XFile(tempPath, mimeType: 'image/png')],
              text:
                  Platform.isIOS ? null : 'What do you think of me? $shareLink',
              sharePositionOrigin: _shareOrigin(context),
            ),
          );
          return;
        } catch (e) {
          debugPrint('Snapchat share failed: $e');
        }
      } else {
        // Instagram Logic
        try {
          final instagramInstalled =
              await _storyChannel.invokeMethod<bool>('isInstagramInstalled') ??
              false;
          if (instagramInstalled) {
            final launchResult = await _storyChannel.invokeMethod<String>(
              'shareToInstagramStory',
              {'imagePath': tempPath, 'attributionUrl': shareLink},
            );
            if (launchResult == 'SUCCESS') return;
          }
        } catch (e) {
          debugPrint('Instagram story share failed: $e');
        }
      }

      // Fallback
      if (!context.mounted) return;
      await SharePlus.instance.share(
        ShareParams(
          files: [XFile(tempPath, mimeType: 'image/png')],
          text: 'What do you think of me? $shareLink',
          sharePositionOrigin: _shareOrigin(context),
        ),
      );
    } catch (e) {
      debugPrint('Error sharing story: $e');
    }
  }

  // Required on iPad, where the share sheet is a popover.
  static Rect? _shareOrigin(BuildContext context) {
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return null;
    return box.localToGlobal(Offset.zero) & box.size;
  }
}

Future<Uint8List> _captureStoryFromHiddenOverlay(
  BuildContext context,
  OnboardingDraft draft,
) async {
  final boundaryKey = GlobalKey();
  final exportRootKey = GlobalKey();
  final completer = Completer<void>();
  late final OverlayEntry entry;
  entry = OverlayEntry(
    builder:
        (_) => Positioned(
          left: -20000,
          top: 0,
          child: RepaintBoundary(
            key: boundaryKey,
            child: SizedBox(
              width: StoryExportWidget.canvasSize.width,
              height: StoryExportWidget.canvasSize.height,
              child: StoryExportWidget(key: exportRootKey, draft: draft),
            ),
          ),
        ),
  );

  // Load the profile photo and the artwork's assets first so none of them is
  // blank in the capture.
  await StoryExportWidget.precacheAssets(context, draft);
  if (!context.mounted) throw StateError('Share context is no longer mounted.');

  Overlay.of(context, rootOverlay: true).insert(entry);
  try {
    await Future.delayed(const Duration(milliseconds: 500));
    final boundary =
        boundaryKey.currentContext?.findRenderObject()
            as RenderRepaintBoundary?;
    if (boundary == null) {
      throw StateError('Export boundary not available.');
    }

    final image = await boundary.toImage(
      pixelRatio: SharePlayingScreen._storyPixelRatio,
    );
    final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
    if (byteData == null) {
      throw StateError('Failed to convert exported image to PNG bytes.');
    }
    completer.complete();
    return byteData.buffer.asUint8List();
  } finally {
    if (!completer.isCompleted) {
      completer.complete();
    }
    entry.remove();
  }
}

class _SharePlayingScreenState extends ConsumerState<SharePlayingScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await SharePlayingScreen.shareStory(
        context,
        ref,
        platform: widget.platform,
      );
      if (mounted) context.go('/home');
    });
  }

  @override
  Widget build(BuildContext context) {
    // Show a minimal loader while capturing silently
    return const Scaffold(
      backgroundColor: Color(0xFF9F6FFF),
      body: Center(
        child: CupertinoActivityIndicator(color: Colors.white, radius: 15),
      ),
    );
  }
}

/// Story artwork from the design "iPhone 16 - 206" (393x852), drawn on a
/// 1080x1920 (9:16) canvas: the blurred DP fills the whole canvas and the
/// design's content is scaled uniformly to the canvas height and centred.
class StoryExportWidget extends StatelessWidget {
  final OnboardingDraft draft;

  /// The DP to draw; defaults to the draft's uploaded photo.
  final ImageProvider? profileImage;

  const StoryExportWidget({super.key, required this.draft, this.profileImage});

  static ImageProvider? _draftPhoto(OnboardingDraft draft) {
    final url = draft.profileImageUrl;
    return url != null && url.isNotEmpty ? NetworkImage(url) : null;
  }

  static const Size canvasSize = Size(1080, 1920);
  static const Size designSize = Size(393, 852);
  static const double _scale = 1920 / 852;

  static const String arrowsAsset = 'assets/images/story_arrows_up.svg';
  static const String linkIconAsset =
      'assets/images/story_link_sticker_icon.svg';

  /// Loads the images and vector assets the story draws, so none of them is
  /// blank when the hidden overlay is captured.
  static Future<void> precacheAssets(
    BuildContext context,
    OnboardingDraft draft,
  ) async {
    final tasks = <Future<void>>[
      for (final path in [arrowsAsset, linkIconAsset])
        () async {
          final loader = SvgAssetLoader(path);
          await svg.cache.putIfAbsent(
            loader.cacheKey(null),
            () => loader.loadBytes(null),
          );
        }(),
      precacheImage(const AssetImage(TImages.emojiMonkey), context),
    ];
    final photo = _draftPhoto(draft);
    if (photo != null) tasks.add(precacheImage(photo, context));
    await Future.wait(
      tasks.map((task) => task.catchError((Object _) {})),
    ).timeout(const Duration(seconds: 5), onTimeout: () => const []);
  }

  @override
  Widget build(BuildContext context) {
    final photo = profileImage ?? _draftPhoto(draft);
    final name = draft.name?.trim() ?? '';

    // The story is captured in an overlay with no Material ancestor, so give
    // it a text style; otherwise Flutter's yellow debug underline shows.
    return DefaultTextStyle(
      style: const TextStyle(decoration: TextDecoration.none),
      child: SizedBox(
        width: canvasSize.width,
        height: canvasSize.height,
        child: Stack(
          fit: StackFit.expand,
          children: [
            const _StoryFallbackBackground(),
            if (photo != null)
              ClipRect(
                child: ImageFiltered(
                  // Design: layer blur 7 on the 393pt frame, scaled up.
                  imageFilter: ui.ImageFilter.blur(
                    sigmaX: 7 * _scale,
                    sigmaY: 7 * _scale,
                    tileMode: TileMode.clamp,
                  ),
                  child: Image(
                    image: photo,
                    key: const Key('story-background-photo'),
                    fit: BoxFit.cover,
                    errorBuilder: (_, _, _) => const _StoryFallbackBackground(),
                  ),
                ),
              ),
            Center(
              child: SizedBox(
                width: designSize.width * _scale,
                height: canvasSize.height,
                child: FittedBox(
                  fit: BoxFit.contain,
                  child: SizedBox.fromSize(
                    size: designSize,
                    child: _StoryContent(name: name, photo: photo),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _StoryFallbackBackground extends StatelessWidget {
  const _StoryFallbackBackground();

  @override
  Widget build(BuildContext context) {
    // Without a photo, a deep brand-purple gradient keeps the lighter purple
    // card and the white text readable.
    return const DecoratedBox(
      key: Key('story-fallback-background'),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFF7737FD), Color(0xFF4A1FB0), Color(0xFF22104F)],
        ),
      ),
    );
  }
}

/// The design's foreground, laid out in its 393x852 coordinates.
class _StoryContent extends StatelessWidget {
  final String name;
  final ImageProvider? photo;
  const _StoryContent({required this.name, required this.photo});

  static const double _frameWidth = 393;

  @override
  Widget build(BuildContext context) {
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Positioned(
          left: 24,
          top: 186,
          child: _StoryProfileCard(name: name, photo: photo),
        ),
        Positioned(
          left: 0,
          right: 0,
          top: 430,
          height: 19,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 2, bottom: 1),
                child: Image.asset(TImages.emojiMonkey, width: 16, height: 16),
              ),
              const SizedBox(width: 4),
              const Text(
                'send anonymously',
                style: TextStyle(
                  fontFamily: TFonts.nunito,
                  fontWeight: FontWeight.w900,
                  fontSize: 14,
                  height: 19 / 14,
                  color: Colors.white,
                ),
              ),
            ],
          ),
        ),
        const Positioned(left: 134, top: 474, child: _StoryTapToPlay()),
        const Positioned(left: 122, top: 525, child: _StoryLinkPlaceholder()),
        Positioned(
          left: 113,
          top: 581,
          width: 167.5722,
          height: 62.2822,
          child: SvgPicture.asset(
            StoryExportWidget.arrowsAsset,
            key: const Key('story-arrows'),
            fit: BoxFit.fill,
          ),
        ),
        const Positioned(
          left: 0,
          width: _frameWidth,
          top: 687,
          child: Text(
            'Hamme',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontFamily: TFonts.nunito,
              fontWeight: FontWeight.w800,
              fontSize: 24,
              height: 33 / 24,
              color: Colors.white,
            ),
          ),
        ),
        const Positioned(
          left: 0,
          width: _frameWidth,
          top: 728,
          child: Opacity(
            opacity: 0.8,
            child: Text(
              'play games  &  meet people',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontFamily: TFonts.schibstedGrotesk,
                fontWeight: FontWeight.w800,
                fontSize: 12,
                height: 15 / 12,
                letterSpacing: -0.72,
                color: Colors.white,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _StoryProfileCard extends StatelessWidget {
  final String name;
  final ImageProvider? photo;
  const _StoryProfileCard({required this.name, required this.photo});

  static const double _width = 345;
  static const double _avatarSize = 120;

  @override
  Widget build(BuildContext context) {
    const avatarFallback = ColoredBox(
      color: Color(0xFFB99BFF),
      child: Center(
        child: Icon(CupertinoIcons.person_solid, size: 64, color: Colors.white),
      ),
    );
    final image = photo;

    return SizedBox(
      width: _width,
      height: 232,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned(
            left: 0,
            right: 0,
            top: 53,
            height: 179,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: const Color(0xFFA678FF),
                borderRadius: BorderRadius.circular(18),
                boxShadow: const [
                  BoxShadow(color: Color(0x40000000), blurRadius: 35),
                ],
              ),
            ),
          ),
          Positioned(
            left: (_width - _avatarSize) / 2,
            top: 0,
            width: _avatarSize,
            height: _avatarSize,
            child: ClipOval(
              child:
                  image != null
                      ? Image(
                        image: image,
                        key: const Key('story-avatar-photo'),
                        fit: BoxFit.cover,
                        errorBuilder: (_, _, _) => avatarFallback,
                      )
                      : avatarFallback,
            ),
          ),
          if (name.isNotEmpty)
            Positioned(
              left: 16,
              right: 16,
              top: 136,
              child: Text(
                name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontFamily: TFonts.nunito,
                  fontWeight: FontWeight.w800,
                  fontSize: 20,
                  height: 27 / 20,
                  color: Colors.white,
                ),
              ),
            ),
          const Positioned(
            left: 0,
            right: 0,
            top: 179,
            height: 53,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.vertical(
                  bottom: Radius.circular(18),
                ),
              ),
              child: Center(
                child: Text(
                  'What do you think of me?',
                  style: TextStyle(
                    fontFamily: TFonts.nunito,
                    fontWeight: FontWeight.w800,
                    fontSize: 18,
                    height: 25 / 18,
                    color: Colors.black,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _StoryTapToPlay extends StatelessWidget {
  const _StoryTapToPlay();

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 118,
      height: 49.8359,
      child: Stack(
        children: [
          const Positioned(
            left: 42,
            top: 29.6963,
            width: 33.7974,
            height: 20.1396,
            child: CustomPaint(painter: _DownTrianglePainter()),
          ),
          Container(
            width: 118,
            height: 35.7167,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: Colors.black,
              borderRadius: BorderRadius.circular(14),
            ),
            child: const Text(
              'Tap to play',
              style: TextStyle(
                fontFamily: TFonts.schibstedGrotesk,
                fontWeight: FontWeight.w800,
                fontSize: 16,
                height: 20 / 16,
                letterSpacing: -0.96,
                color: Colors.white,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _DownTrianglePainter extends CustomPainter {
  const _DownTrianglePainter();

  @override
  void paint(Canvas canvas, Size size) {
    final path =
        Path()
          ..moveTo(0, 0)
          ..lineTo(size.width, 0)
          ..lineTo(size.width / 2, size.height)
          ..close();
    canvas.drawPath(path, Paint()..color = Colors.black);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class _StoryLinkPlaceholder extends StatelessWidget {
  const _StoryLinkPlaceholder();

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const Key('story-link-placeholder'),
      width: 149,
      height: 52,
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFD9D9D9), width: 3),
      ),
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          // Offsets are the design's, less the 3pt inner border.
          Positioned(
            left: 12.331 - 3,
            top: 13 - 3,
            width: 22.6069,
            height: 26,
            child: SvgPicture.asset(
              StoryExportWidget.linkIconAsset,
              fit: BoxFit.fill,
            ),
          ),
          const Positioned(
            left: 36 - 3,
            top: 14 - 3,
            width: 106,
            child: Text(
              'PLACE LINK\nSTICKER HERE',
              maxLines: 2,
              softWrap: false,
              overflow: TextOverflow.visible,
              style: TextStyle(
                fontFamily: TFonts.nunito,
                fontWeight: FontWeight.w900,
                fontSize: 14,
                height: 12 / 14,
                color: Colors.black,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
