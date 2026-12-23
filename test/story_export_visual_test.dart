import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hamme_app/features/home/presentation/screens/share_playing_screen.dart';
import 'package:hamme_app/providers/onboarding_providers.dart';

// Design "iPhone 16 - 206" is 393x852; the story canvas is 1080x1920, so the
// design is scaled by 1920 / 852 and centred horizontally.
const double _scale = 1920 / 852;
const double _left = (1080 - 393 * _scale) / 2;

Offset _canvas(double x, double y) => Offset(_left + x * _scale, y * _scale);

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
    expect(avatar.top, closeTo(186 * _scale, 0.5));
    expect(avatar.center.dx, closeTo(540, 0.5));

    expect(find.text('Sofia'), findsOneWidget);
    expect(find.text('What do you think of me?'), findsOneWidget);
    expect(find.text('send anonymously'), findsOneWidget);
    expect(find.text('Tap to play'), findsOneWidget);
    expect(find.text('PLACE LINK\nSTICKER HERE'), findsOneWidget);
    expect(find.text('Hamme'), findsOneWidget);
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
      tester.getRect(find.text('Hamme')).top,
      closeTo(_canvas(0, 687).dy, 0.5),
    );
    // Keep clear of the top and bottom edges, where the apps draw controls.
    expect(avatar.top, greaterThan(400));
    expect(
      tester.getRect(find.text('play games  &  meet people')).bottom,
      lessThan(1700),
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
}
