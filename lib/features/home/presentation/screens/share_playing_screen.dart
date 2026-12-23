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
      final imageBytes = await _captureStoryFromHiddenOverlay(
        context,
        draft,
        platform,
      );

      final timestamp = DateTime.now().millisecondsSinceEpoch;
      final tempDirectory = await getTemporaryDirectory();
      final tempPath = '${tempDirectory.path}/hamme_story_$timestamp.png';
      await File(tempPath).writeAsBytes(imageBytes);

      final session = ref.read(authControllerProvider).value;
      final shareCode = session?.user.shareCode;
      final shareLink = AppConstants.buildUserShareLink(shareCode);
      final shareUrl = AppConstants.buildUserShareUrl(shareCode);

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
              {'imagePath': tempPath, 'attributionUrl': shareUrl},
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
              {'imagePath': tempPath, 'attributionUrl': shareUrl},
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
  String? platform,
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
              child: StoryExportWidget(
                key: exportRootKey,
                draft: draft,
                platform: platform,
              ),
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

  /// 'snapchat', or Instagram for anything else, like [SharePlayingScreen].
  final String? platform;

  const StoryExportWidget({
    super.key,
    required this.draft,
    this.profileImage,
    this.platform,
  });

  /// Text in the dashed box where the user puts the link sticker; null leaves
  /// only the dashes, without the white fill.
  static String? stickerText(String? platform) =>
      platform == 'snapchat' ? null : 'PLACE LINK\nSTICKER HERE';

  /// Outline of the "Hamme" name.
  static const Color nameOutlineColor = Color(0xFF000000);

  static ImageProvider? _draftPhoto(OnboardingDraft draft) {
    final url = draft.profileImageUrl;
    return url != null && url.isNotEmpty ? NetworkImage(url) : null;
  }

  static const Size canvasSize = Size(1080, 1920);
  static const Size designSize = Size(393, 852);
  static const double _scale = 1920 / 852;

  /// The card and texts are drawn larger than the design frame, so they fill
  /// the story; the frame's empty top and bottom fall outside the picture.
  static const double contentScale = 2.718;
  static const double contentTop = -178;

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
            Positioned(
              left: (canvasSize.width - designSize.width * contentScale) / 2,
              top: contentTop,
              width: designSize.width * contentScale,
              height: designSize.height * contentScale,
              child: FittedBox(
                child: SizedBox.fromSize(
                  size: designSize,
                  child: _StoryContent(
                    name: name,
                    photo: photo,
                    stickerText: stickerText(platform),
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
  final String? stickerText;
  const _StoryContent({
    required this.name,
    required this.photo,
    required this.stickerText,
  });

  static const double _frameWidth = 393;
  static const TextStyle _nameStyle = TextStyle(
    fontFamily: TFonts.nunito,
    fontWeight: FontWeight.w800,
    fontSize: 24,
    height: 33 / 24,
  );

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
        const Positioned(left: 104, top: 474, child: _StoryAnonymousBubble()),
        Positioned(
          left: 122,
          top: 525,
          child: _StoryLinkPlaceholder(text: stickerText),
        ),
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
        // Same outlined name as in InboxShareExportWidget.
        Positioned(
          left: 0,
          width: _frameWidth,
          top: 687,
          child: Stack(
            alignment: Alignment.center,
            children: [
              Text(
                'Hamme',
                style: _nameStyle.copyWith(
                  foreground:
                      Paint()
                        ..style = PaintingStyle.stroke
                        ..strokeWidth = 8
                        ..color = StoryExportWidget.nameOutlineColor,
                ),
              ),
              Text('Hamme', style: _nameStyle.copyWith(color: Colors.white)),
            ],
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

class _StoryAnonymousBubble extends StatelessWidget {
  const _StoryAnonymousBubble();

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 185,
      height: 49.8359,
      child: Stack(
        children: [
          const Positioned(
            left: 68,
            top: 29.6963,
            width: 49,
            height: 20.1396,
            child: CustomPaint(painter: _DownTrianglePainter()),
          ),
          Container(
            width: 185,
            height: 35.7167,
            decoration: BoxDecoration(
              color: Colors.black,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Image.asset(TImages.emojiMonkey, width: 20, height: 20),
                const SizedBox(width: 3),
                const Text(
                  'Send anonymously',
                  style: TextStyle(
                    fontFamily: TFonts.schibstedGrotesk,
                    fontWeight: FontWeight.w800,
                    fontSize: 16,
                    height: 20 / 16,
                    letterSpacing: -0.96,
                    color: Colors.white,
                  ),
                ),
              ],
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
  final String? text;
  const _StoryLinkPlaceholder({required this.text});

  @override
  Widget build(BuildContext context) {
    final text = this.text;
    return Container(
      key: const Key('story-link-placeholder'),
      width: 149,
      height: 52,
      decoration: BoxDecoration(
        // White only behind the text (Instagram). Without text (Snapchat) the
        // photo shows through the dashes, like the design.
        color: text == null ? null : Colors.white,
        borderRadius: BorderRadius.circular(12),
      ),
      child: CustomPaint(
        painter: const _DashedBorderPainter(),
        child:
            text == null
                ? null
                : Stack(
                  clipBehavior: Clip.none,
                  children: [
                    Positioned(
                      left: 12.331,
                      top: 13,
                      width: 22.6069,
                      height: 26,
                      child: SvgPicture.asset(
                        StoryExportWidget.linkIconAsset,
                        fit: BoxFit.fill,
                      ),
                    ),
                    Positioned(
                      left: 36,
                      top: 16,
                      width: 106,
                      child: Text(
                        text,
                        maxLines: 2,
                        softWrap: false,
                        overflow: TextOverflow.visible,
                        style: const TextStyle(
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
      ),
    );
  }
}

/// The design's grey 3pt border: 40 dashes of 6pt, with a gap in the middle of
/// each side.
class _DashedBorderPainter extends CustomPainter {
  const _DashedBorderPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final rect = (Offset.zero & size).deflate(1.5);
    const radius = Radius.circular(10.5);
    final path =
        Path()
          ..moveTo(rect.center.dx, rect.top)
          ..lineTo(rect.right - radius.x, rect.top)
          ..arcToPoint(Offset(rect.right, rect.top + radius.y), radius: radius)
          ..lineTo(rect.right, rect.bottom - radius.y)
          ..arcToPoint(
            Offset(rect.right - radius.x, rect.bottom),
            radius: radius,
          )
          ..lineTo(rect.left + radius.x, rect.bottom)
          ..arcToPoint(
            Offset(rect.left, rect.bottom - radius.y),
            radius: radius,
          )
          ..lineTo(rect.left, rect.top + radius.y)
          ..arcToPoint(Offset(rect.left + radius.x, rect.top), radius: radius)
          ..close();
    final paint =
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3
          ..color = const Color(0xFFD9D9D9);
    final metric = path.computeMetrics().single;
    final step = metric.length / 40;
    for (var i = 0; i < 40; i++) {
      final middle = (i + 0.5) * step;
      canvas.drawPath(metric.extractPath(middle - 3, middle + 3), paint);
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
