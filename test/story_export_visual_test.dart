import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hamme_app/features/home/presentation/screens/share_playing_screen.dart';
import 'package:hamme_app/providers/onboarding_providers.dart';
import 'package:shared_preferences/shared_preferences.dart';

// Design "iPhone 16 - 206" is 393x852; it is drawn zoomed in on the 1080x1920
// story canvas, centred horizontally.
const double _scale = StoryExportWidget.contentScale;
const double _left = (1080 - 393 * _scale) / 2;

Offset _canvas(double x, double y) =>
    Offset(_left + x * _scale, StoryExportWidget.contentTop + y * _scale);

Future<void> _loadFonts(WidgetTester tester) async {
  await tester.runAsync(() async {
    for (final family in ['Nunito', 'Schibsted Grotesk']) {
      await (FontLoader(family)..addFont(
        rootBundle.load(
          'assets/fonts/${family.replaceAll(' ', '')}-VariableFont_wght.ttf',
        ),
      )).load();
    }
  });
}

Future<void> _pumpStory(
  WidgetTester tester,
  GlobalKey key,
  StoryExportWidget story,
) async {
  await _loadFonts(tester);
  await tester.pumpWidget(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      home: Align(
        alignment: Alignment.topLeft,
        child: RepaintBoundary(key: key, child: story),
      ),
    ),
  );
  await tester.runAsync(() async {
    await StoryExportWidget.precacheAssets(key.currentContext!, story.draft);
    for (final image in tester.widgetList<Image>(find.byType(Image))) {
      await precacheImage(image.image, key.currentContext!);
    }
  });
  await tester.pumpAndSettle();
}

Future<void> _maybeWritePng(WidgetTester tester, GlobalKey key, String name) {
  if (Platform.environment['RENDER_UI'] != '1') return Future.value();
  return tester.runAsync(() async {
    final boundary =
        key.currentContext!.findRenderObject() as RenderRepaintBoundary;
    final image = await boundary.toImage();
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    final directory = Directory('${Directory.systemTemp.path}/hamme-ui-review');
    await directory.create(recursive: true);
    await File(
      '${directory.path}/$name.png',
    ).writeAsBytes(bytes!.buffer.asUint8List());
    image.dispose();
  });
}

/// The exported picture, as the share flow captures it.
Future<(ui.Image, ByteData)> _export(WidgetTester tester, GlobalKey key) async {
  final result = await tester.runAsync(() async {
    final boundary =
        key.currentContext!.findRenderObject() as RenderRepaintBoundary;
    final image = await boundary.toImage();
    return (image, (await image.toByteData())!);
  });
  addTearDown(result!.$1.dispose);
  return result;
}

/// Counts the pixels of [color] (0xRRGGBB) in [rect] of an exported picture.
int _count((ui.Image, ByteData) export, Rect rect, int color) {
  final (image, bytes) = export;
  var count = 0;
  for (var y = rect.top.ceil(); y < rect.bottom.floor(); y++) {
    for (var x = rect.left.ceil(); x < rect.right.floor(); x++) {
      if (bytes.getUint32((y * image.width + x) * 4) >> 8 == color) count++;
    }
  }
  return count;
}

void main() {
  testWidgets('story export follows the "iPhone 16 - 206" layout on 9:16', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1080, 1920);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final oldShadows = debugDisableShadows;
    debugDisableShadows = false;
    addTearDown(() => debugDisableShadows = oldShadows);

    final key = GlobalKey();
    // STORY_PHOTO=<png/jpg> renders a real DP; read it outside fake async.
    final photoPath = Platform.environment['STORY_PHOTO'];
    final photoBytes =
        photoPath == null
            ? null
            : await tester.runAsync(() => File(photoPath).readAsBytes());
    await _pumpStory(
      tester,
      key,
      StoryExportWidget(
        draft: const OnboardingDraft(name: 'Sofia'),
        profileImage:
            photoBytes != null
                ? MemoryImage(photoBytes)
                : const AssetImage('assets/images/logo.png'),
      ),
    );

    expect(
      tester.getSize(find.byType(StoryExportWidget)),
      StoryExportWidget.canvasSize,
    );
    // The DP is the full-canvas blurred background and the round avatar.
    expect(
      tester.getRect(find.byKey(const Key('story-background-photo'))),
      Offset.zero & StoryExportWidget.canvasSize,
    );
    expect(find.byType(ImageFiltered), findsOneWidget);
    final avatar = tester.getRect(find.byKey(const Key('story-avatar-photo')));
    expect(avatar.width, closeTo(120 * _scale, 0.5));
    expect(avatar.top, closeTo(_canvas(0, 186).dy, 0.5));
    expect(avatar.center.dx, closeTo(540, 0.5));

    expect(find.text('Sofia'), findsOneWidget);
    expect(find.text('What do you think of me?'), findsOneWidget);
    expect(find.text('Send anonymously'), findsOneWidget);
    expect(find.text('send anonymously'), findsNothing);
    expect(find.text('Tap to play'), findsNothing);
    expect(find.text('PLACE LINK\nSTICKER HERE'), findsOneWidget);
    // The black outline and the white name on top of it.
    expect(find.text('Hamme'), findsNWidgets(2));
    expect(find.text('play games  &  meet people'), findsOneWidget);

    final sticker = tester.getRect(
      find.byKey(const Key('story-link-placeholder')),
    );
    expect(sticker.topLeft.dx, closeTo(_canvas(122, 525).dx, 0.5));
    expect(sticker.topLeft.dy, closeTo(_canvas(122, 525).dy, 0.5));
    expect(sticker.width, closeTo(149 * _scale, 0.5));
    expect(sticker.height, closeTo(52 * _scale, 0.5));
    expect(find.byType(SvgPicture), findsNWidgets(2));
    expect(
      tester.getRect(find.text('Hamme').first).top,
      closeTo(_canvas(0, 687).dy, 0.5),
    );
    expect(
      tester.getRect(find.text('Hamme').last),
      tester.getRect(find.text('Hamme').first),
    );
    // Keep clear of the top and bottom edges, where the apps draw controls.
    expect(avatar.top, greaterThan(250));
    expect(
      tester.getRect(find.text('play games  &  meet people')).bottom,
      lessThan(1880),
    );
    expect(tester.takeException(), isNull);
    await _maybeWritePng(tester, key, 'story-photo-1080');
    debugDisableShadows = oldShadows;
  });

  testWidgets('story export falls back to a gradient without a DP', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1080, 1920);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final oldShadows = debugDisableShadows;
    debugDisableShadows = false;
    addTearDown(() => debugDisableShadows = oldShadows);

    final key = GlobalKey();
    await _pumpStory(
      tester,
      key,
      const StoryExportWidget(draft: OnboardingDraft()),
    );

    expect(find.byKey(const Key('story-fallback-background')), findsOneWidget);
    expect(find.byKey(const Key('story-background-photo')), findsNothing);
    expect(find.byType(ImageFiltered), findsNothing);
    expect(find.text('What do you think of me?'), findsOneWidget);
    expect(find.text('PLACE LINK\nSTICKER HERE'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await _maybeWritePng(tester, key, 'story-fallback-1080');
    debugDisableShadows = oldShadows;
  });

  for (final photo in [true, false]) {
    testWidgets('only the Instagram picture has the white box and text '
        '(${photo ? 'with' : 'without'} a DP)', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1080, 1920);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);

      for (final platform in ['instagram', 'snapchat']) {
        final isInstagram = platform == 'instagram';
        final key = GlobalKey();
        final photoPath = Platform.environment['STORY_PHOTO'];
        final photoBytes =
            photoPath == null
                ? null
                : await tester.runAsync(() => File(photoPath).readAsBytes());
        await _pumpStory(
          tester,
          key,
          StoryExportWidget(
            draft: const OnboardingDraft(name: 'Sofia'),
            platform: platform,
            profileImage:
                !photo
                    ? null
                    : photoBytes != null
                    ? MemoryImage(photoBytes)
                    : const AssetImage('assets/images/logo.png'),
          ),
        );
        expect(
          find.text('PLACE LINK\nSTICKER HERE'),
          isInstagram ? findsOneWidget : findsNothing,
        );
        expect(find.text('Send anonymously'), findsOneWidget);
        expect(find.byKey(const Key('story-arrows')), findsOneWidget);

        final export = await _export(tester, key);
        expect(export.$1.width, 1080);
        expect(export.$1.height, 1920);

        final box = tester.getRect(
          find.byKey(const Key('story-link-placeholder')),
        );
        // Grey dashes in both: a solid border would be over 6000 pixels.
        expect(_count(export, box, 0xD9D9D9), inInclusiveRange(2400, 5400));
        // Inside them, Instagram has text on white; Snapchat shows the photo.
        final inside = box.deflate(6 * _scale);
        final area =
            (inside.right.floor() - inside.left.ceil()) *
            (inside.bottom.floor() - inside.top.ceil());
        final white = _count(export, inside, 0xFFFFFF);
        final fill =
            tester
                .widget<Container>(
                  find.byKey(const Key('story-link-placeholder')),
                )
                .decoration;
        expect(
          (fill! as BoxDecoration).color,
          isInstagram ? Colors.white : isNull,
        );
        if (isInstagram) {
          expect(white, greaterThan(area ~/ 2));
          expect(_count(export, inside, 0x000000), greaterThan(1000));
          expect(_count(export, inside, 0x00CAFF), greaterThan(500));
        } else {
          // The logo used as the DP has some white of its own.
          expect(white, photo ? lessThan(area ~/ 4) : 0);
        }

        // White letters with a black outline around them.
        final name = tester.getRect(find.text('Hamme').last);
        expect(_count(export, name, 0x000000), greaterThan(3000));
        expect(_count(export, name, 0xFFFFFF), greaterThan(1000));
        expect(tester.takeException(), isNull);
        await _maybeWritePng(
          tester,
          key,
          'story-$platform-${photo ? 'photo' : 'fallback'}-1080',
        );
      }
    });
  }

  testWidgets('sharing captures the picture of the chosen platform', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    for (final platform in ['instagram', 'snapchat']) {
      await tester.pumpWidget(
        ProviderScope(
          key: ValueKey(platform),
          child: MaterialApp(home: SharePlayingScreen(platform: platform)),
        ),
      );
      // Loading the assets takes at most 5 seconds; then the picture appears.
      final story = find.byType(StoryExportWidget);
      for (var i = 0; i < 51 && story.evaluate().isEmpty; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(tester.widget<StoryExportWidget>(story).platform, platform);
      // Leave before the capture, so nothing is shared.
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
    }
  });
}
